#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## File-type Provider Handler
##
## This 
##
#################################################################
#################################################################

package App::IPSetMgr::Provider::File;

$App::IPSetMgr::Provider::File::VERSION = '1.0';

use App::IPSetMgr::Provider::base;
use base qw(App::IPSetMgr::Provider::base);

use File::Watch;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
        {
            # For commands that could support a file
            'filename'          => undef,
            'filter'            => undef,
        } );

    return $self;
}

sub
open
{
    my $self = shift;
    # Open files and prepare for action
    $self->_fh( File::Watch->new( 'filename' => $self->filename, 'filter' => $self->filter ) );
}

sub
preflight_check
{
    my $self = shift;

    $self->print( "preflight_check: ", $self->Dump )
        if $self->debug;

    # check we have minimum number of parameters for this
    $self->fail( 1, "Setname not defined" )
        if ! $self->setname;
    $self->_set( $self->require_valid_setname( $self->setname ) );

    $self->fail( 1, "Input file not defined ", $self->filename )
        if ! $self->filename;

    $self->open;

#    $self->print( $self->Dump )
#        if $self->debug;

    return 1;
}

sub
reload
{
    my $self = shift;

    # we close and re-open
    if ( $self->_fh )
    {
        $self->close;
        $self->open;
    }
}

#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Provider::File> - tail of file

=head1 SYNOPSIS

...

=head1 OPTIONS

=head1 VERSION

version 1.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
