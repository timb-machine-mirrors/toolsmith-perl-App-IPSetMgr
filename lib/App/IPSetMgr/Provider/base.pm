#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## Base class for Provider Handler.
##
#################################################################
#################################################################

package App::IPSetMgr::Provider::base;

$App::IPSetMgr::Provider::base::VERSION = '1.0';

use App::IPSetMgr::Common::core;
use base qw(App::IPSetMgr::Common::core);

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
        {
            'source'            => undef,
            'comment'           => undef,

            # and where does it go
            'setname'           => undef,
            '_set'              => undef,

            # Default handler will either use the whole line after chomping,
            # or perform split on whitespace
            'field'             => undef,
            'fh'                => undef,

        } );

    return $self;
}

sub
get_read_handles
{
    my $self = shift;
    return $self->fh
        if $self->fh;
    return;
}

sub
open
{
    my $self = shift;
    $self->fh( undef );
}

sub
close
{
    my $self = shift;
    $self->fh( undef );
}

sub
clean_ip
{
    my $self = shift;
    return App::IPSetMgr::Util::IP->new( shift );
}

sub
parse_line
{
    my $self = shift;
    my $line = shift;

    chomp $line;

    $line = (split /\s+/, $line)[$self->field]
        if undef != $self->field;

    return $self->clean_ip( $line );
}

sub
action_ips
{
    my $self = shift;
    $self->print( "action_ips: ", map { $_->Dump; } @_ );
    $self->_set->add_ip_entries( $self->comment, $self->source, @_ );
}

sub
poll
{
    my $self = shift;
    # Example, probably want additional filtering on this
    my ($line,$ip);
    print STDERR "In poll\n"
        if $self->debug;
    if ($self->fh)
    {
        # either a File::Watch like object, or a file handle in nonblocking
        while( defined( $line = $self->fh->getline ) )
        {
            print STDERR "got line $line\n"
                if $self->debug;
            $self->action_ips( $ip )
                if $ip = $self->parse_line( $line );
        }
    }
}

sub
preflight_check
{
    my $self = shift;

    $self->close;
    # return fail
    return 0;
}

#################################################################
#################################################################

#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Provider::base> - base class for Provider modules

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
