#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## File-type Input Handler
##
## This 
##
#################################################################
#################################################################

package App::IPSetMgr::Input::File;

$App::IPSetMgr::Input::File::VERSION = '1.0';

use App::IPSetMgr::Input::base;
use base qw(App::IPSetMgr::Input::base);

use File::Watch;

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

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

    return undef
        if ! $self->main;

    return $self;
}

sub
preflight_check
{
    my $self = shift;

    # Open files and prepare for action
    $self->_fh( File::Watch->new( 'filename' => $self->filename, 'filter' => $self->filter ) );
}


#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Input::File> - tail of file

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
